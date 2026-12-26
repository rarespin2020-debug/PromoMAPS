import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/config.dart';

/// Displays PromoMAPS's GDPR Privacy Policy, Terms of Use, Non-Affiliation &
/// Trademark Notice, DSA Notice-and-Action / Retailer Takedown SLA, and
/// Romanian / EU Consumer Protection links (ANPC, SAL, ANSPDCP).
class LegalScreen extends StatelessWidget {
  const LegalScreen({super.key});

  Future<void> _openExternal(BuildContext context, String rawUrl) async {
    final uri = Uri.tryParse(rawUrl);
    if (uri == null || uri.scheme != 'https') return;
    try {
      final opened = await launchUrl(uri, mode: LaunchMode.externalApplication);
      if (!opened && context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not open link on this device.')),
        );
      }
    } on Object {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not open link on this device.')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final webBase = AppConfig.publicWebBaseUrl;
    return Scaffold(
      appBar: AppBar(title: const Text('Legal, privacy & takedown')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
        children: [
          _LegalSection(
            title: 'Independent Service & Trademarks',
            subtitle: 'Non-affiliation notice · Romanian Law 84/1998',
            body: 'PromoMAPS is an independent informational aggregator and is NOT '
                'affiliated with, sponsored by, or endorsed by Kaufland, Lidl, '
                'Auchan, Carrefour, Penny, or any displayed retailer. All trademarks, '
                'store names, and product visuals belong to their respective owners '
                'and are displayed strictly for factual identification with direct '
                'links to each retailer\'s official public offer page.',
            textTheme: textTheme,
          ),
          _LegalSection(
            title: 'Privacy Policy (GDPR & Law 190/2018)',
            subtitle: '0 ad/tracking SDKs · 16+ minimum age for accounts',
            body: 'PromoMAPS snaps location queries to an approximate ~500 m '
                'privacy grid on-device and never stores GPS movement history on '
                'servers. Account sign-in is optional and intended for users aged '
                '16+ (Romanian GDPR consent age). Subprocessors: Google Firebase '
                'Authentication & Hosting (Google Ireland Ltd.), OpenStreetMap / '
                'OpenFreeMap & Esri (map tiles), and Google Drive (installer '
                'downloads). Export (JSON) or permanently delete your account '
                'anytime in Settings -> Account or online at /cont.html. '
                'Supervisory authority: ANSPDCP (www.dataprotection.ro).',
            textTheme: textTheme,
          ),
          _LegalSection(
            title: 'Terms of Use & Consumer Protection (EU Omnibus)',
            subtitle: 'Informational prices only · PromoMAPS is not a seller',
            body: 'PromoMAPS does not sell products, process payments, or enter into '
                'purchase contracts. Promotional prices, reference prices, and '
                'validity dates reflect public retailer offers at the displayed '
                'last-verified timestamp. Shelf prices, store stock, and retailer '
                'loyalty-card conditions (e.g. Kaufland Card, Lidl Plus, PENNY Card) '
                'always take legal precedence in store.',
            textTheme: textTheme,
          ),
          _LegalSection(
            title: 'DSA Notice & Action / Retailer Opt-Out (<24h SLA)',
            subtitle: 'Single point of contact: support@promomap.ro (RO/EN)',
            body: 'Under Regulation (EU) 2022/2065 (Digital Services Act), '
                'retailers, IP holders, and users can request immediate correction '
                'or removal of any offer, image, or entire chain via '
                'support@promomap.ro. Verified retailer opt-out requests trigger '
                'PromoMAPS\'s remote kill switch (disabled_chain_ids) within 24 hours '
                '(target <15 min) with no app update required. PromoMAPS\'s automated '
                'sync enforces robots.txt rules automatically.',
            textTheme: textTheme,
          ),
          _LegalSection(
            title: 'Merchant Submissions Terms',
            subtitle: 'For independent & partner stores submitting offers',
            body: 'Participating merchants warrant that submitted promotional '
                'prices, 30-day lowest reference prices, and validity windows '
                'comply with OG 99/2000 and EU Omnibus price-reduction rules, '
                'and that they hold rights to any submitted text or images. '
                'Inaccurate or expired offers are removed upon report.',
            textTheme: textTheme,
          ),
          _LegalSection(
            title: 'Operator & Consumer Redress (ANPC / SAL / EU)',
            subtitle: 'PromoMAPS România · Satu Mare, Romania',
            body: 'Service: PromoMAPS România (Free informational release) · '
                'Satu Mare, Romania · Contact: support@promomap.ro · '
                'Web: $webBase.\n'
                'Romanian Consumer Protection (ANPC): https://anpc.ro/ · '
                'Alternative Dispute Resolution (SAL): https://anpc.ro/ce-este-sal/ · '
                'EU Consumer Redress Portal: https://consumer-redress.ec.europa.eu/ · '
                'Data Protection Authority (ANSPDCP): https://www.dataprotection.ro/.',
            textTheme: textTheme,
          ),
          const SizedBox(height: 4),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              OutlinedButton.icon(
                onPressed: () => _openExternal(context, '$webBase/privacy.html'),
                icon: const Icon(Icons.privacy_tip_outlined, size: 18),
                label: const Text('Full Privacy Policy'),
              ),
              OutlinedButton.icon(
                onPressed: () => _openExternal(context, '$webBase/terms.html'),
                icon: const Icon(Icons.gavel_outlined, size: 18),
                label: const Text('Full Terms'),
              ),
              OutlinedButton.icon(
                onPressed: () => _openExternal(context, 'https://anpc.ro/'),
                icon: const Icon(Icons.open_in_new, size: 18),
                label: const Text('ANPC'),
              ),
              OutlinedButton.icon(
                onPressed: () =>
                    _openExternal(context, 'https://anpc.ro/ce-este-sal/'),
                icon: const Icon(Icons.open_in_new, size: 18),
                label: const Text('SAL'),
              ),
              OutlinedButton.icon(
                onPressed: () =>
                    _openExternal(context, 'https://www.dataprotection.ro/'),
                icon: const Icon(Icons.open_in_new, size: 18),
                label: const Text('ANSPDCP'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _LegalSection extends StatelessWidget {
  const _LegalSection({
    required this.title,
    required this.subtitle,
    required this.body,
    required this.textTheme,
  });

  final String title;
  final String subtitle;
  final String body;
  final TextTheme textTheme;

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
                subtitle,
                style: textTheme.bodySmall?.copyWith(
                  color: Theme.of(context).colorScheme.primary,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 8),
              Text(body, style: textTheme.bodyMedium),
            ],
          ),
        ),
      );
}

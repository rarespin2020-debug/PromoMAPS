import 'package:flutter/material.dart';

import '../../data/models/promotion.dart';
import 'promotion_detail_screen.dart';
import 'store_screen.dart';

Future<void> showPromotionSheet(
  BuildContext context,
  Promotion promotion,
) =>
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      backgroundColor: Theme.of(context).colorScheme.surface,
      builder: (context) => FractionallySizedBox(
        heightFactor: 0.92,
        child: PromotionDetailScreen(
          promotion: promotion,
          onStoreTap: () => showStoreSheet(context, promotion),
        ),
      ),
    );

Future<void> showStoreSheet(
  BuildContext context,
  Promotion promotion,
) =>
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      backgroundColor: Theme.of(context).colorScheme.surface,
      builder: (context) => FractionallySizedBox(
        heightFactor: 0.92,
        child: StoreScreen(
          promotion: promotion,
          onPromotionTap: (offer) => showPromotionSheet(context, offer),
        ),
      ),
    );

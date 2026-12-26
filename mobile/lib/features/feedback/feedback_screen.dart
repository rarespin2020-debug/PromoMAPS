import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/config.dart';
import '../../core/providers.dart';

class FeedbackScreen extends ConsumerStatefulWidget {
  const FeedbackScreen({super.key});

  @override
  ConsumerState<FeedbackScreen> createState() => _FeedbackScreenState();
}

class _FeedbackScreenState extends ConsumerState<FeedbackScreen> {
  final _controller = TextEditingController();
  bool _sending = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final message = _controller.text.trim();
    if (message.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            const SnackBar(content: Text('Please enter your feedback first.')),
          );
      }
      return;
    }
    if (message.length > 2000) {
      if (mounted) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            const SnackBar(
              content: Text('Feedback must be 2000 characters or fewer.'),
            ),
          );
      }
      return;
    }
    setState(() => _sending = true);
    try {
      if (AppConfig.hasRemoteBackend) {
        await Supabase.instance.client.from('product_feedback').insert({
          'message': message,
        });
      } else {
        final db = ref.read(appDatabaseProvider);
        final raw = await db.readPreference('local_product_feedback_v1');
        final items = raw == null || raw.isEmpty
            ? <Object?>[]
            : (jsonDecode(raw) as List<dynamic>).cast<Object?>().toList();
        items.add({
          'message': message,
          'created_at': DateTime.now().toUtc().toIso8601String(),
        });
        if (items.length > 50) items.removeRange(0, items.length - 50);
        await db.writePreference('local_product_feedback_v1', jsonEncode(items));
      }
      if (!mounted) return;
      _controller.clear();
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(
              AppConfig.hasRemoteBackend
                  ? 'Thank you for your feedback.'
                  : 'Thank you! Feedback saved. You can also reach us at ${AppConfig.supportEmail}.',
            ),
          ),
        );
    } on Exception {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('[APP-006] Could not submit feedback.'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Feedback')),
        body: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            const Text(
              'Please avoid including names, contact details, or other sensitive information.',
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _controller,
              minLines: 5,
              maxLines: 8,
              maxLength: 2000,
              decoration: const InputDecoration(
                labelText: 'Your feedback',
                border: OutlineInputBorder(),
              ),
            ),
            FilledButton(
              onPressed: _sending ? null : _send,
              child: Text(_sending ? 'Sending…' : 'Send feedback'),
            ),
          ],
        ),
      );
}

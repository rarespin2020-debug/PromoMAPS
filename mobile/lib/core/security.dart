/// Client-side URL, input, and transport security helpers.
abstract final class SafeUrl {
  static final RegExp _ipv4Literal = RegExp(r'^(\d{1,3}\.){3}\d{1,3}$');
  static final RegExp _numericHost = RegExp(r'^(0x[0-9a-f]+|\d+)$', caseSensitive: false);

  static const Set<String> _trustedUpdateHosts = {
    'promomaps.web.app',
    'promoro.web.app',
    'promoro.firebaseapp.com',
    'promomap-satumare-d7c1e.web.app',
    'promomap-satumare-d7c1e.firebaseapp.com',
    'promomap.ro',
    'www.promomap.ro',
    'github.com',
    'objects.githubusercontent.com',
    'drive.google.com',
    'play.google.com',
    'apps.apple.com',
  };

  /// Parses an app-update URL from remote config and accepts ONLY strict HTTPS
  /// links pointing to PromoMAPS's official update/store domains so a tampered
  /// config feed cannot redirect users to an untrusted installer host.
  static Uri? parseTrustedUpdateUri(String? raw) {
    final uri = parseExternalHttpsUri(raw);
    if (uri == null) return null;
    final host = uri.host.toLowerCase().trim();
    if (!_trustedUpdateHosts.contains(host)) return null;
    return uri;
  }

  /// Parses an untrusted external link and returns a strict HTTPS [Uri] only if
  /// it targets a public host without embedded credentials or local/private IPs.
  static Uri? parseExternalHttpsUri(String? raw) {
    final trimmed = raw?.trim();
    if (trimmed == null || trimmed.isEmpty || trimmed.length > 2048) {
      return null;
    }
    if (trimmed.contains(RegExp(r'[\u0000-\u001F\u007F]'))) {
      return null;
    }
    final uri = Uri.tryParse(trimmed);
    if (uri == null ||
        uri.scheme.toLowerCase() != 'https' ||
        !uri.hasAuthority ||
        uri.userInfo.isNotEmpty) {
      return null;
    }
    final host = uri.host.toLowerCase().trim();
    if (host.isEmpty || isPrivateOrLocalHost(host)) {
      return null;
    }
    if (uri.hasPort && uri.port != 443) {
      return null;
    }
    return uri;
  }

  /// Returns true for localhost, link-local, RFC1918, ULA, or numeric host literals.
  static bool isPrivateOrLocalHost(String rawHost) {
    final host = rawHost.toLowerCase().replaceAll('[', '').replaceAll(']', '');
    if (host.isEmpty ||
        host == 'localhost' ||
        host == 'ip6-localhost' ||
        host.endsWith('.localhost') ||
        host.endsWith('.local') ||
        host.endsWith('.internal') ||
        host.endsWith('.home.arpa') ||
        host.endsWith('.arpa') ||
        _numericHost.hasMatch(host)) {
      return true;
    }
    if (_ipv4Literal.hasMatch(host)) {
      final octets = host.split('.').map(int.tryParse).toList(growable: false);
      if (octets.length != 4 || octets.any((o) => o == null || o < 0 || o > 255)) {
        return true;
      }
      final a = octets[0]!;
      final b = octets[1]!;
      final c = octets[2]!;
      if (a == 0 ||
          a == 10 ||
          a == 127 ||
          (a == 100 && b >= 64 && b <= 127) ||
          (a == 169 && b == 254) ||
          (a == 172 && b >= 16 && b <= 31) ||
          (a == 192 && b == 0 && c == 0) ||
          (a == 192 && b == 168) ||
          (a == 198 && (b == 18 || b == 19)) ||
          a >= 224) {
        return true;
      }
      return false;
    }
    if (host.contains(':')) {
      // Block IPv6 loopback, unspecified, IPv4-mapped (::ffff:), link-local (fe80::/10),
      // ULA (fc00::/7), multicast (ff00::/8), and embedded private IPv4 literals.
      if (host == '::' ||
          host == '::1' ||
          host.startsWith('::ffff:') ||
          host.contains(':ffff:') ||
          host.startsWith('fc') ||
          host.startsWith('fd') ||
          host.startsWith('fe8') ||
          host.startsWith('fe9') ||
          host.startsWith('fea') ||
          host.startsWith('feb') ||
          host.startsWith('ff') ||
          host.contains('127.0.0.1') ||
          host.contains('169.254.') ||
          host.contains('192.168.') ||
          host.contains('10.')) {
        return true;
      }
    }
    return !host.contains('.');
  }
}

/// Redacts exact decimal GPS coordinates and email/user identifiers before logging.
abstract final class PrivacyLogSanitizer {
  static final RegExp _coordPair = RegExp(
    r'(-?\d{1,3}\.\d{4,})(?:\s*[,;/]\s*|\s+)(-?\d{1,3}\.\d{4,})',
  );
  static final RegExp _labeledCoord = RegExp(
    r'\b(lat(?:itude)?|lng|lon(?:gitude)?)\s*[:=]\s*-?\d{1,3}\.\d{3,}',
    caseSensitive: false,
  );
  static final RegExp _uuid = RegExp(
    r'\b[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}\b',
  );

  static String sanitize(String message) {
    return message
        .replaceAll(_coordPair, '[REDACTED_COORDS]')
        .replaceAll(_labeledCoord, r'$1=[REDACTED]')
        .replaceAll(_uuid, '[REDACTED_ID]');
  }

  /// Returns true when the string contains unredacted high-precision coordinates.
  static bool containsExactCoordinates(String message) =>
      _coordPair.hasMatch(message) || _labeledCoord.hasMatch(message);
}
